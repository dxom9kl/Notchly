import AppKit
import Metal
import SwiftUI
@main
struct OpticsTests {
    @MainActor static func checkMagnification(_ texture:CGImage,area:CGRect,vertical:Bool) {
        let paint = vertical
            ? CGRect(x:area.minX,y:area.minY-8,width:area.width,height:area.height+40)
            : CGRect(x:area.minX-32,y:area.minY,width:area.width+40,height:area.height)
        let span = DockLensSpan(area,painting:paint,vertical:vertical)
        precondition(span.before == 32 && span.after == 8)
        let view = span.draw(texture,radius:15).frame(width:paint.width,height:paint.height)
        let renderer = ImageRenderer(content:view)
        renderer.scale = 2
        guard let image = renderer.cgImage else { fatalError("No magnified texture") }
        let prior = NSBitmapImageRep(cgImage:texture), next = NSBitmapImageRep(cgImage:image)
        // The ends moved by different distances. Samples in the neck and
        // either side of the midpoint must stay fixed in screen coordinates.
        for d in [-104,-32,-1,0,1,32,104] {
            let x = prior.pixelsWide/2+(vertical ? 0:d)
            let y = prior.pixelsHigh/2+(vertical ? d:0)
            let a = prior.colorAt(x:x,y:y)!.usingColorSpace(.sRGB)!
            let b = next.colorAt(x:x+(vertical ? 0:64),y:y+(vertical ? 64:0))!.usingColorSpace(.sRGB)!
            precondition(b.alphaComponent > 0.98 && abs(a.redComponent-b.redComponent) < 0.015 &&
                         abs(a.blueComponent-b.blueComponent) < 0.015, "Refraction moved at \(d)")
        }
    }
    static func main() async {
        let modes = DockTheme.allCases.filter { DockOptics($0,dark:true) != nil }
        precondition(modes == [.aurora,.clear,.frost,.prism,.spectrum])
        let vivid = DockOptics(.spectrum,dark:true)!
        precondition(vivid.split == 0.22 && vivid.saturation == 2.2)
        precondition(DockOptics(.frost,dark:false)!.edge == 0)
        let tray = CGRect(x:12,y:8,width:480,height:50)
        let frame = CGRect(x:84,y:57,width:280,height:86)
        let card = DockBackdrop.preview(frame,above:tray)
        precondition(card.region == frame && card.sampleTray == tray && card.sample && card.file == nil)
        precondition(!DockLensSource.panel(frame).sample)
        guard let panel = DockLensSource.panel(frame,tray:tray).resolve() else { fatalError("Missing card geometry") }
        precondition(panel.region == frame && panel.file == nil && !panel.sample)
        precondition(!DockLensSource.flyout(tray:tray,card:frame,region:frame).sample)
        precondition(DockLensSource.flyout(tray:.zero,card:frame,region:frame).resolve() == nil)
        precondition(DockLensSource.joined(tray:tray,card:frame,preview:false).resolve() == nil)
        precondition(DockLensSource.backdrop(card).resolve() == card)
        precondition(DockLensSource.backdrop(card).sample)
        if MTLCreateSystemDefaultDevice() == nil { print("No GPU. Verified five material definitions only.");return }
        let dest = ProcessInfo.processInfo.environment["NOTCHLY_TEST_MEDIA"].map { URL(fileURLWithPath:$0) }
        for dark in [false,true] {
            var rendered = Set<Data>()
            for t in modes {
                guard let glass = await DockRefraction.shared.render(t,underlay:.swatch,dark:dark,corner:9) else { fatalError("GPU render \(t)") }
                precondition(glass.width == 194 && glass.height == 78)
                let again = await DockRefraction.shared.render(t,underlay:.swatch,dark:dark,corner:9)
                precondition(glass === again)
                let tones = DockGlassTone()
                tones.store(glass,for:tray,t,dark)
                precondition(tones.color(tray,t,dark) != .clear)
                precondition(tones.color(tray,t,!dark) == .clear)
                precondition(tones.color(tray.offsetBy(dx:960,dy:0),t,dark) == .clear)
                let bitmap = NSBitmapImageRep(cgImage:glass)
                let data = bitmap.representation(using:.png,properties:[:])!
                precondition(bitmap.colorAt(x:80,y:34)!.alphaComponent > 0.98)
                precondition(bitmap.colorAt(x:0,y:0)!.alphaComponent < 0.02)
                rendered.insert(data)
                if let dest {
                    try! data.write(to:dest.appendingPathComponent(t.id+(dark ? "-dark":"-light")+".png"))
                }
            }
            precondition(rendered.count == 5)
        }
        // Only the moving SwiftUI shape clips an extrusion. The Metal pass
        // must not introduce a second rim across its open base.
        guard let liquid = await DockRefraction.shared.render(.spectrum,underlay:card,dark:true,corner:0),
              let floating = await DockRefraction.shared.render(.spectrum,underlay:card,dark:true,corner:24) else {
            fatalError("Missing card optics")
        }
        precondition(liquid.width == 560 && liquid.height == 172)
        let open = NSBitmapImageRep(cgImage:liquid)
        precondition(open.colorAt(x:0,y:0)!.alphaComponent > 0.98)
        precondition(open.colorAt(x:559,y:171)!.alphaComponent > 0.98)
        precondition(NSBitmapImageRep(cgImage:floating).colorAt(x:0,y:0)!.alphaComponent < 0.02)
        let repeated = await DockRefraction.shared.render(.spectrum,underlay:card,dark:true,corner:0)
        precondition(repeated === liquid)
        // Only the rim is drawn by Metal. The center must stay transparent
        // for the live lens, even over highly patterned wallpaper.
        guard let rim = await DockRefraction.shared.render(.spectrum,underlay:panel,dark:true,corner:24) else {
            fatalError("Missing card rim")
        }
        let standalone = NSBitmapImageRep(cgImage:rim)
        if let dest {
            try! standalone.representation(using:.png,properties:[:])!.write(to:dest.appendingPathComponent("rim.png"))
        }
        precondition(standalone.colorAt(x:rim.width/2,y:rim.height/2)!.alphaComponent < 0.01)
        precondition(standalone.colorAt(x:rim.width/2,y:0)!.alphaComponent > 0.1)
        for edge in DockEdge.allCases {
            let vertical = edge.vertical
            let rail = vertical ? CGRect(x:-200,y:8,width:50,height:480):tray
            let face = vertical ? CGRect(x:edge == .left ? -151:-285,y:80,width:86,height:280):frame
            let source = DockLensSource.joined(tray:rail,card:face,preview:true)
            precondition(source.sample && !DockLensSource.joined(tray:rail,card:face,preview:false).sample)
            let area = rail.union(face)
            guard let input = source.resolve(),input.region == area,input.sampleTray == rail,
                  let joined = await DockRefraction.shared.render(.spectrum,underlay:input,dark:true,corner:15) else {
                fatalError("Missing joined optics for \(edge)")
            }
            let image = NSBitmapImageRep(cgImage:joined)
            checkMagnification(joined,area:area,vertical:vertical)
            precondition(image.colorAt(x:0,y:0)!.alphaComponent > 0.98)
            // Probe the same world-space point on bottom, left and right.
            // The center of the bridge must be as smooth as the wallpaper.
            func level(_ d:CGFloat) -> CGFloat {
                let x = vertical ? (edge == .left ? rail.maxX+d:rail.minX-d):face.midX
                let y = vertical ? face.midY:rail.maxY+d
                let c = image.colorAt(x:Int((x-area.minX)*2),y:Int((area.maxY-y)*2))!
                precondition(c.alphaComponent > 0.98)
                return (c.redComponent+c.blueComponent+c.greenComponent)/3
            }
            let seam = (-10...10).map { level(CGFloat($0)*0.5) }
            precondition(seam.max()!-seam.min()! < 0.04,"Visible inner edge for \(edge): \(seam)")
            precondition(level(84.5) > level(72)+0.09,"Missing outer card highlight for \(edge)")
            precondition(level(-49.5) > level(-37)+0.09,"Missing outer tray highlight for \(edge)")

            var region = face.insetBy(dx:-28,dy:-28)
            if edge == .left { region.origin.x += 28 }
            if vertical { region.size.width -= 28 } else { region.origin.y += 28; region.size.height -= 28 }
            guard var popup = DockLensSource.flyout(tray:rail,card:face,region:region).resolve() else {
                fatalError("Missing popup geometry")
            }
            precondition(popup.file == nil && !popup.sample && popup.join == .init(tray:rail,card:face))
            popup.scale = 2
            guard let film = await DockRefraction.shared.render(.spectrum,underlay:popup,dark:true,corner:15) else {
                fatalError("Missing popup refraction on \(edge)")
            }
            precondition(film.width == Int(region.width*2) && film.height == Int(region.height*2))
            let cached = await DockRefraction.shared.render(.spectrum,underlay:popup,dark:true,corner:15)
            precondition(film === cached)
            var shifted = popup
            shifted.region = region.offsetBy(dx:1200,dy:-800)
            shifted.desktop = shifted.region
            let shiftedFace = face.offsetBy(dx:1200,dy:-800)
            shifted.join = .init(tray:rail.offsetBy(dx:1200,dy:-800),card:shiftedFace)
            let translated = await DockRefraction.shared.render(.spectrum,underlay:shifted,dark:true,corner:15)
            precondition(translated === film)
            shifted.join = .init(tray:rail.offsetBy(dx:vertical ? 1200:1208,dy:vertical ? -792:-800),card:shiftedFace)
            let distinct = await DockRefraction.shared.render(.spectrum,underlay:shifted,dark:true,corner:15)
            precondition(distinct != nil && distinct !== film)
            let bitmap = NSBitmapImageRep(cgImage:film)
            if let dest {
                try! bitmap.representation(using:.png,properties:[:])!.write(to:dest.appendingPathComponent("flyout-\(edge).png"))
            }
            func sample(_ d:CGFloat,_ along:CGFloat = 0) -> CGFloat {
                let x = vertical ? (edge == .left ? rail.maxX+d:rail.minX-d):face.midX+along
                let y = vertical ? face.midY+along:rail.maxY+d
                return bitmap.colorAt(x:Int((x-region.minX)*2),y:Int((region.maxY-y)*2))!.alphaComponent
            }
            let foot = (0...8).map { sample(CGFloat($0)/2) }
            precondition(foot.max()! < 0.01,"Popup has a bottom rim on \(edge)")
            precondition(sample(84.5) > sample(72)+0.08,"Missing popup glint on \(edge)")
            for along:CGFloat in [-85,0,85] {
                precondition(sample(38,along) < 0.01,"An image covers the live glass on \(edge)")
            }
        }
        await DockRefraction.shared.clear()
        async let one = DockRefraction.shared.render(.spectrum,underlay:card,dark:true,corner:0)
        async let two = DockRefraction.shared.render(.spectrum,underlay:card,dark:true,corner:0)
        let (first,second) = await (one,two)
        precondition(first != nil && first === second && first !== liquid,"Concurrent cold renders share one fresh image")
        await DockRefraction.shared.clear()
        print("PASS Metal renders, joined and popup optics on three edges, presets and warm texture cache")
    }
}
