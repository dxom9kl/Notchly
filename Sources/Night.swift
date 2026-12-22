import SwiftUI

/// Hills at night: the scene of the installer, in the app and in the window of the disk image.
struct Night: View {
    /// The moon with the arrow stands between the hamster and the Applications folder. Its center and radius are parts of the width.
    var moon = CGPoint(x: 0.5, y: 0.3)
    var radius: CGFloat = 0.075
    /// Where the hills begin, as a part of the height.
    var horizon: CGFloat = 0.6

    var body: some View {
        Canvas { context, size in
            let all = CGRect(origin: .zero, size: size)
            context.fill(Path(all), with: .linearGradient(
                Gradient(stops: [.init(color: Self.color(0x2B2566), location: 0), .init(color: Self.color(0x5B3FA6), location: 0.42),
                                 .init(color: Self.color(0xB56BC8), location: 0.78), .init(color: Self.color(0xF7A08F), location: 1)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height * (horizon + 0.12))))
            for star in 0..<46 {
                let x = Self.random(star, 12.9898), y = Self.random(star, 78.233)
                let side = 1 + 1.3 * x * y
                context.fill(Path(ellipseIn: CGRect(x: x * size.width, y: y * size.height * horizon * 0.85, width: side, height: side)),
                             with: .color(.white.opacity(0.3 + 0.5 * y)))
            }
            let center = CGPoint(x: moon.x * size.width, y: moon.y * size.width), reach = radius * size.width
            context.fill(Path(all), with: .radialGradient(Gradient(colors: [Self.color(0xFFF3E2).opacity(0.42), .clear]),
                                                          center: center, startRadius: reach * 0.6, endRadius: reach * 3))
            context.fill(Path(ellipseIn: CGRect(x: center.x - reach, y: center.y - reach, width: reach * 2, height: reach * 2)),
                         with: .color(Self.color(0xFFF3E2)))
            // The first hill is neither light nor dark: the Finder writes the names of the files on it, in black or in white.
            for (hill, look) in [(0x8F63C6, 0), (0x6B47A8, 0.38), (0x46327F, 0.6), (0x2A2160, 0.8)].enumerated() {
                let step = CGFloat(hill), top = (horizon + look.1 * (1 - horizon)) * size.height
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height))
                for x in stride(from: 0, through: size.width + 4, by: 4) {
                    let turn = x / size.width * .pi * 2
                    let wave = sin(turn * (0.9 + 0.28 * step) + step * 2.1) * 0.026 + sin(turn * (1.9 + 0.3 * step) + step * 1.3) * 0.013
                    path.addLine(to: CGPoint(x: x, y: top + wave * size.height))
                }
                path.addLine(to: CGPoint(x: size.width + 4, y: size.height))
                context.fill(path, with: .color(Self.color(look.0)))
            }
            let arrow = Text(Image(systemName: "arrow.right")).font(.system(size: reach * 0.88, weight: .bold)).foregroundStyle(Self.color(0x6B47A8))
            context.draw(arrow, at: center)
        }
    }

    private static func color(_ hex: Int) -> Color {
        Color(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }

    /// The same stars every time.
    private static func random(_ index: Int, _ seed: Double) -> CGFloat {
        let value = sin(Double(index + 1) * seed) * 43758.5453
        return CGFloat(value - value.rounded(.down))
    }
}

/// The cutout of the display, hanging from the upper edge.
struct NotchOutline: Shape {
    var corner: CGFloat = 10

    func path(in rect: CGRect) -> Path {
        let flare = corner * 0.6
        var path = Path()
        path.move(to: CGPoint(x: rect.minX - flare, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.minY + flare), control: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - corner))
        path.addQuadCurve(to: CGPoint(x: rect.minX + corner, y: rect.maxY), control: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - corner, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY - corner), control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + flare))
        path.addQuadCurve(to: CGPoint(x: rect.maxX + flare, y: rect.minY), control: CGPoint(x: rect.maxX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}
