import ImageIO
import SwiftUI

/// The hamster of the app icon. It can wear big headphones and doze.
/// Everything is drawn over NotchlyMark.png in its own 512-point space.
struct Hamster: View {
    let side: CGFloat
    var headphones = false
    var asleep = false
    /// Only the head in a circle, for the narrow strip beside the camera.
    var headOnly = false

    // Load each illustration on first use. Even at 130% on Retina the larger slot needs only 318 pixels.
    static let record = illustration("NotchlyMusic")
    static let folder = illustration("NotchlyFiles")

    private static func illustration(_ name: String) -> NSImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 320,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let url = Bundle.main.url(forResource: name, withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return NotchlyMark.artwork }
        let points = NSSize(width: CGFloat(thumbnail.width) / 2, height: CGFloat(thumbnail.height) / 2)
        return NSImage(cgImage: thumbnail, size: points)
    }

    var body: some View {
        Canvas { context, size in
            var c = context
            c.scaleBy(x: size.width / 512, y: size.width / 512)
            if headOnly {
                c.clip(to: Path(ellipseIn: Self.square))
                c.translateBy(x: 256, y: 256)
                c.scaleBy(x: 1.42, y: 1.42)
                c.translateBy(x: -256, y: -196)
            }
            Self.artwork(c)
            if asleep { Self.closeEyes(c) }
            if headphones { Self.headphones(c) }
            if asleep { Self.snore(c) }
        }
        .frame(width: side, height: side)
        .overlay {
            if headOnly { Circle().strokeBorder(cream, lineWidth: max(1, side * 0.035)) }
        }
        .accessibilityHidden(true)
    }

    private static let square = CGRect(x: 0, y: 0, width: 512, height: 512)

    private static func artwork(_ c: GraphicsContext) {
        c.draw(Image(nsImage: NotchlyMark.artwork).resizable().interpolation(.high), in: square)
    }

    private static func closeEyes(_ c: GraphicsContext) {
        let left = Path {
            $0.move(to: .init(x: 174, y: 192))
            $0.addLine(to: .init(x: 237, y: 201))
            $0.addCurve(to: .init(x: 174, y: 192), control1: .init(x: 232, y: 231), control2: .init(x: 184, y: 228))
        }
        let right = Path {
            $0.move(to: .init(x: 339, y: 190))
            $0.addLine(to: .init(x: 276, y: 199))
            $0.addCurve(to: .init(x: 339, y: 190), control1: .init(x: 281, y: 229), control2: .init(x: 329, y: 227))
        }
        for eye in [left, right] {
            c.fill(eye, with: .color(ink))
            c.stroke(eye, with: .color(ink), style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
        }
        let lids = Path {
            $0.move(to: .init(x: 180, y: 202))
            $0.addQuadCurve(to: .init(x: 233, y: 206), control: .init(x: 205, y: 225))
            $0.move(to: .init(x: 281, y: 205))
            $0.addQuadCurve(to: .init(x: 334, y: 200), control: .init(x: 309, y: 224))
        }
        c.stroke(lids, with: .color(cream), style: StrokeStyle(lineWidth: 7, lineCap: .round))
    }

    private static func snore(_ c: GraphicsContext) {
        for (x, y, size) in [(421.0, 126.0, 27.0), (430, 100, 34), (401, 78, 43)] {
            c.draw(Text(verbatim: "z").font(.system(size: size, weight: .heavy, design: .rounded)).foregroundStyle(obLilac),
                   at: CGPoint(x: x, y: y))
        }
    }

    private static func headphones(_ c: GraphicsContext) {
        // The top of the smoke, the earring and the star would show in pieces beside the band.
        c.fill(Path(CGRect(x: 100, y: 82, width: 40, height: 70)), with: .color(ink))
        c.fill(Path(CGRect(x: 370.5, y: 112, width: 18, height: 28)), with: .color(ink))
        c.fill(Path(ellipseIn: CGRect(x: 381, y: 95, width: 30, height: 30)), with: .color(ink))

        let band = Path {
            $0.move(to: .init(x: 113, y: 190))
            $0.addCurve(to: .init(x: 256, y: 52), control1: .init(x: 113, y: 104), control2: .init(x: 174, y: 52))
            $0.addCurve(to: .init(x: 399, y: 190), control1: .init(x: 338, y: 52), control2: .init(x: 399, y: 104))
        }
        c.stroke(band, with: .color(ink), style: StrokeStyle(lineWidth: 28))
        c.stroke(band, with: .color(obLilac), style: StrokeStyle(lineWidth: 18))

        // The band goes behind the ears, so both ears of the picture are drawn again on top of it.
        let ear = Path {
            $0.move(to: .init(x: 140, y: 150))
            $0.addLine(to: .init(x: 142, y: 128))
            $0.addCurve(to: .init(x: 173, y: 91), control1: .init(x: 142, y: 106), control2: .init(x: 155, y: 91))
            $0.addCurve(to: .init(x: 206, y: 128), control1: .init(x: 192, y: 91), control2: .init(x: 206, y: 107))
            $0.addLine(to: .init(x: 206, y: 150))
            $0.closeSubpath()
        }
        for shape in [ear, ear.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 512.5, ty: 0))] {
            var c = c
            c.clip(to: shape)
            artwork(c)
        }

        let cushion = Path(roundedRect: CGRect(x: 126, y: 160, width: 27, height: 80), cornerRadius: 13)
        let cup = Path(roundedRect: CGRect(x: 87, y: 150, width: 50, height: 100), cornerRadius: 23)
        let shine = Path(roundedRect: CGRect(x: 99, y: 174, width: 7, height: 52), cornerRadius: 3.5)
        for mirrored in [false, true] {
            var c = c
            if mirrored {
                c.translateBy(x: 512, y: 0)
                c.scaleBy(x: -1, y: 1)
            }
            c.stroke(cushion, with: .color(ink), lineWidth: 11)
            c.stroke(cup, with: .color(ink), lineWidth: 12)
            c.fill(cushion, with: .color(cream))
            c.stroke(cup, with: .color(ink), lineWidth: 5)
            c.fill(cup, with: .color(obLilac))
            c.fill(shine, with: .color(.white.opacity(0.55)))
        }
    }
}
