import AppKit

// Place the original artwork on the standard macOS rounded square.
let source = URL(fileURLWithPath: CommandLine.arguments[1])
let folder = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
guard let image = NSBitmapImageRep(data: try Data(contentsOf: source))?.cgImage,
      image.width == image.height else { fatalError("Expected a square PNG") }

func icon(side: Int) throws -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
    let bounds = CGRect(x: 0, y: 0, width: side, height: side)
    context.clear(bounds)
    context.interpolationQuality = .high
    // macOS 26 shrinks icons of any other shape onto a light gray tile.
    // Continue the artwork's own background color to the tile's edges instead.
    let margin = CGFloat(side) * 3 / 32
    let tile = bounds.insetBy(dx: margin, dy: margin)
    let radius = tile.width * 0.2356
    context.setFillColor(CGColor(srgbRed: 21 / 255, green: 19 / 255, blue: 26 / 255, alpha: 1))
    context.addPath(CGPath(roundedRect: tile, cornerWidth: radius, cornerHeight: radius, transform: nil))
    context.fillPath()
    let inset = tile.width * 0.043
    context.draw(image, in: tile.insetBy(dx: inset, dy: inset))
    return bitmap.representation(using: .png, properties: [:])!
}

// Leave out the 16 and 32 pixel pictures: macOS 26 adds the gray tile to them,
// but not to a larger picture that it scales down itself.
for size in [32, 128, 256, 512] {
    for scale in 1...2 where size * scale > 32 {
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try icon(side: size * scale).write(to: folder.appendingPathComponent(name))
    }
}
