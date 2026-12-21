import AppKit

// The same setting sun is used for the status mark and the application.
func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func icon(_ side: Int) throws -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let scale = CGFloat(side) / 1024
    ctx.cgContext.scaleBy(x: scale, y: scale)
    let square = NSBezierPath(roundedRect: NSRect(x: 96, y: 96, width: 832, height: 832), xRadius: 196, yRadius: 196)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowBlurRadius = 27 * scale
    shadow.shadowOffset = NSSize(width: 0, height: -14 * scale)
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.set()
    color(0x160f2c).setFill()
    square.fill()
    NSGraphicsContext.restoreGraphicsState()
    square.addClip()
    NSGradient(colors: [color(0xff937f),color(0xaa71f4),color(0x432d93),color(0x181537)])!.draw(in:square,angle:90)
    let sun = NSBezierPath(ovalIn: NSRect(x: 303, y: 281, width: 418, height: 418))
    NSGradient(colors: [color(0xff7c61),color(0xffca91),color(0xfff8d7)])!.draw(in:sun,angle:90)
    func wave(_ y: CGFloat, _ a: CGPoint, _ b: CGPoint, _ end: CGFloat, _ colors:[Int]) {
        let path = NSBezierPath()
        path.move(to:.init(x: 94,y:y))
        path.curve(to:.init(x:930,y:end),controlPoint1:a,controlPoint2:b)
        path.line(to:.init(x:930,y:90));path.line(to:.init(x:94,y:90));path.close()
        NSGradient(colors:colors.map(color))!.draw(in:path,angle:20)
    }
    wave(482, .init(x: 340,y:660),.init(x: 570,y:242),522, [0x312980,0x9660f8,0xc189ff])
    wave(349, .init(x: 462,y:195),.init(x: 582,y:630),582, [0x4a3ec7,0x29236b,0x171632])
    wave(409, .init(x: 389,y:480),.init(x: 710,y:134),240, [0x11112b,0x241857,0x4631a1])
    for (x,y,r) in [(706,719,38),(300,748,17),(805,659,10),(216,604,10)] {
        let p = NSBezierPath()
        p.move(to: .init(x: x, y: y+r))
        p.curve(to:.init(x:x+r,y:y),controlPoint1:.init(x:x+5,y:y+6),controlPoint2:.init(x:x+7,y:y+5))
        p.curve(to:.init(x:x,y:y-r),controlPoint1:.init(x:x+7,y:y-5),controlPoint2:.init(x:x+5,y:y-6))
        p.curve(to:.init(x:x-r,y:y),controlPoint1:.init(x:x-5,y:y-6),controlPoint2:.init(x:x-7,y:y-5))
        p.curve(to:.init(x:x,y:y+r),controlPoint1:.init(x:x-7,y:y+5),controlPoint2:.init(x:x-5,y:y+6))
        NSColor.white.setFill();p.fill()
    }
    NSColor.white.withAlphaComponent(0.23).setStroke();square.lineWidth=9;square.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using:.png,properties:[:])!
}
let folder = URL(fileURLWithPath:CommandLine.arguments[1], isDirectory:true)
for size in [16,32,128,256,512] {
    for s in 1...2 {
        let filename = "icon_\(size)x\(size)" + (s==2 ? "@2x" : "") + ".png"
        try icon(size*s).write(to:folder.appendingPathComponent(filename))
    }
}
