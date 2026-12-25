import SwiftUI
import ImageIO

/// The two transparent sheets are decoded only when someone opens a ZXC preview or Dock.
enum GhoulArt {
    private static func sheet(_ name:String, limit:Int) -> CGImage? {
        guard let url = Bundle.main.url(forResource:name,withExtension:"png"),
              let source = CGImageSourceCreateWithURL(url as CFURL,nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source,0,[
            kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceThumbnailMaxPixelSize:limit,
            kCGImageSourceShouldCacheImmediately:true
        ] as CFDictionary)
    }
    static let portraits:[CGImage] = {
        guard let pair = sheet("ZXC",limit:768) else { return [] }
        let width = pair.width/2
        return (0..<2).compactMap { pair.cropping(to:CGRect(x:width*$0,y:0,width:width,height:pair.height)) }
    }()
    static let tiles:[CGImage] = {
        guard let atlas = sheet("ZXCIcons",limit:1402) else { return [] }
        // The gutters in this sheet vary by a few pixels. Leave a transparent rim.
        let columns = [165,434,700,966,1236], rows = [162,431,693,959]
        return (0..<20).compactMap { i in
            atlas.cropping(to:CGRect(x:columns[i%5]-130,y:rows[i/5]-130,width:260,height:260))
        }
    }()

    // Prefer the bundle's filename so localized titles and user aliases still match.
    static func appKey(name:String,path:String?,glyph:String) -> String? {
        guard glyph == "app" || glyph == "app.fill" || glyph == "face.smiling" else { return nil }
        let title = path.map { ($0 as NSString).lastPathComponent } ?? name
        let key = title.lowercased()
        return key.hasSuffix(".app") ? String(key.dropLast(4)):key
    }

    static func index(name:String,path:String?,glyph:String) -> Int? {
        if glyph == "trash" || glyph == "trash.fill" { return 19 }
        if glyph == "folder.fill" { return 18 }
        guard let key = appKey(name:name,path:path,glyph:glyph) else { return nil }
        switch key {
        case "finder": return 0
        case "system settings","system preferences": return 1
        case "find my","findmy": return 2
        case "safari","safari technology preview": return 3
        case "telegram","telegram desktop","ayugram": return 4
        case "visual studio code","code","visual studio code - insiders": return 5
        case "google chrome","chrome","google chrome beta","google chrome dev","google chrome canary": return 6
        case "calculator": return 7
        case "shortcuts": return 8
        case "music","apple music": return 9
        case "app store","appstore": return 10
        case "claude": return 11
        case "terminal","iterm","iterm2","warp": return 12
        case "spotify": return 13
        case "discord","discord canary","discord ptb": return 14
        case "iphone mirroring","screencontinuity": return 15
        case "steam","steam_osx": return 16
        case "dota 2","dota2": return 17
        default: return nil
        }
    }
}

struct GhoulIcon: View {
    let name:String
    let path:String?
    let glyph:String
    let image:NSImage?
    let side:CGFloat

    var body:some View {
        Group {
            if let index = GhoulArt.index(name:name,path:path,glyph:glyph), GhoulArt.tiles.count == 20 {
                Image(decorative:GhoulArt.tiles[index],scale:1).resizable().interpolation(.high)
                    .overlay(alignment:.topTrailing) {
                        if glyph == "trash.fill" {
                            Circle().fill(DockTheme.ghoul.accent).frame(width:side*0.16,height:side*0.16)
                                .padding(side*0.06)
                        }
                    }
            } else {
                let key = GhoulArt.appKey(name:name,path:path,glyph:glyph) ?? ""
                GhoulTileView(tile:GhoulTileCache.shared.tile(key,source:image),glyph:glyph,key:key,side:side)
            }
        }.frame(width:side*0.9,height:side*0.9)
    }
}

private struct GhoulTileView: View {
    @ObservedObject var tile:GhoulTileCache.Tile
    let glyph:String
    let key:String
    let side:CGFloat

    var body:some View {
        if let image = tile.image {
            Image(decorative:image,scale:1).resizable().interpolation(.high)
        } else {
            ZStack {
                if let base = GhoulMetal.graphite {
                    Image(decorative:base,scale:1).resizable()
                }
                if let initial = key.first {
                    Text(String(initial).uppercased())
                        .font(.system(size:side*0.53,weight:.bold,design:.rounded))
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .foregroundStyle(LinearGradient(stops:[
                            .init(color:.white,location:0),.init(color:Color(white:0.65),location:0.67),
                            .init(color:DockTheme.ghoul.accent,location:0.68),.init(color:Color(red:0.7,green:0,blue:0.1),location:1)
                        ],startPoint:.topLeading,endPoint:.bottomTrailing))
                } else {
                    Image(systemName:glyph).resizable().scaledToFit()
                        .foregroundStyle(LinearGradient(colors:[.white,Color(white:0.6)],startPoint:.topLeading,endPoint:.bottomTrailing))
                        .padding(side*0.19)
                }
            }
        }
    }
}

/// Work in coordinates along the rail and outward towards the desktop. Only the
/// kagune turn the corner. The portraits always stay upright, even on a side Dock.
struct GhoulPlate:View {
    let edge:DockEdge
    let room:CGFloat?
    let contrast:Bool
    private var vertical:Bool { edge.vertical }
    private var outward:UnitPoint { vertical ? (edge == .left ? .trailing:.leading):.top }
    private var inward:UnitPoint { vertical ? (edge == .left ? .leading:.trailing):.bottom }

    var body:some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            let depth = vertical ? w:h
            let extra = room ?? 0
            let length = (vertical ? h:w) + 2*extra
            let shape = RoundedRectangle(cornerRadius:depth*0.3,style:.continuous)
            shape.fill(LinearGradient(colors:DockTheme.ghoul.colors,startPoint:outward,endPoint:inward))
                .overlay {
                    shape.strokeBorder(LinearGradient(colors:[.white.opacity(0.48),Color(white:0.18),DockTheme.ghoul.accent],
                                                      startPoint:outward,endPoint:inward),lineWidth:1)
                    if contrast { shape.strokeBorder(.white,lineWidth:1.5) }
                }
                .frame(width:vertical ? w:length,height:vertical ? length:h)
                .shadow(color:DockTheme.ghoul.accent.opacity(0.32),radius:4,y:1)
                .position(x:w/2,y:h/2)
            if let room, depth > 0, length > 0 {
                Canvas { context,_ in
                    ribbons(&context,length,depth)
                    portraits(&context,length,depth,room)
                }
                .frame(width:vertical ? depth*2:length,height:vertical ? length:depth*2)
                .position(x:vertical ? (edge == .left ? w:0):w/2,y:vertical ? h/2:0)
                .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }

    private func ribbons(_ c:inout GraphicsContext,_ length:CGFloat,_ depth:CGFloat) {
        let height = min(depth*0.64,length*0.105)
        let origin = min(0.09,depth*0.34/length)
        func point(_ x:CGFloat,_ y:CGFloat) -> CGPoint {
            let u = x*length, v = height*y
            switch edge {
            case .bottom:return CGPoint(x:u,y:depth-v)
            case .left:return CGPoint(x:depth+v,y:u)
            case .right:return CGPoint(x:depth-v,y:u)
            }
        }
        func arc(_ start:CGFloat,_ end:CGFloat,_ strength:CGFloat) {
            let span = end-start
            var curve = Path()
            curve.move(to:point(start,0))
            curve.addCurve(to:point(end,0.01),control1:point(start+span*0.46,strength*1.94),
                           control2:point(start+span*0.62,0.02))
            var blade = curve
            blade.addCurve(to:point(start,-0.05),control1:point(start+span*0.56,0.04),
                           control2:point(start+span*0.39,strength*1.25))
            blade.closeSubpath()
            let red = Gradient(colors:[0x370512,0xb40b27,0x42030f,0x950219,0x37030a,0x21050b].map(Color.init(dock:)))
            c.fill(blade,with:.linearGradient(red,startPoint:point(start,0),endPoint:point(end,0)))
            let edge = Gradient(colors:[.red,.pink.opacity(0.86),.red,.black.opacity(0.4)])
            c.stroke(curve,with:.linearGradient(edge,startPoint:point(start,0),endPoint:point(end,0)),lineWidth:0.7)
            var strands = c
            strands.clip(to:blade)
            for i in 1...4 {
                let f = CGFloat(i)/5
                var vein = Path()
                vein.move(to:point(start,0))
                vein.addCurve(to:point(end,0),control1:point(start+span*(0.46-f*0.07),strength*(1.94-f*0.69)),
                              control2:point(start+span*0.57,0.04))
                strands.stroke(vein,with:.color(i.isMultiple(of:2) ? .black.opacity(0.4):.red.opacity(0.6)),lineWidth:0.58)
            }
        }
        arc(origin,0.55,1)
        arc(origin,0.39,0.61)
        arc(1-origin,0.46,0.59)
        if length > depth*4 {
            for (x,y) in [(0.24,1.06),(0.37,0.76),(0.46,0.37),(0.64,0.53),(0.79,0.78)] {
                let a = CGFloat(x), b = CGFloat(y), s = height*0.19/length
                var petal = Path()
                petal.move(to:point(a,b))
                petal.addQuadCurve(to:point(a+s,b+0.15),control:point(a+s,b))
                petal.addQuadCurve(to:point(a,b),control:point(a,b+0.12))
                c.fill(petal,with:.color(DockTheme.ghoul.accent))
            }
        }
    }

    private func portraits(_ c:inout GraphicsContext,_ length:CGFloat,_ depth:CGFloat,_ room:CGFloat) {
        let overlap = vertical ? min(depth*0.36,room*0.34+depth*0.12) : room*0.73+depth*0.07
        let size = min(length*0.5,depth+overlap)
        for (i,image) in GhoulArt.portraits.enumerated() {
            let along = i == 0 ? 0:length-size
            let rect: CGRect
            switch edge {
            case .bottom:rect = CGRect(x:along,y:depth+overlap-size,width:size,height:size)
            case .left:rect = CGRect(x:depth-overlap,y:along,width:size,height:size)
            case .right:rect = CGRect(x:depth+overlap-size,y:along,width:size,height:size)
            }
            var layer = c
            if vertical && ((edge == .left) == (i == 0)) {
                layer.translateBy(x:2*rect.midX,y:0)
                layer.scaleBy(x:-1,y:1)
            }
            layer.draw(Image(decorative:image,scale:1),in:rect)
        }
    }
}
