import SwiftUI

/// Drops out of the notch when a charger is connected: the plug snaps on and wakes the hamster up.
struct PowerCard: View {
    let state: PowerState
    var still = false
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation(paused: still)) { context in
            PowerScene(state: state, time: still ? 60 : context.date.timeIntervalSince(start))
        }
    }
}

/// One moment of the animation. It depends only on the time, so any moment can be drawn on its own.
struct PowerScene: View {
    /// When the magnet pulls the plug in.
    static let contact = 0.64
    private static let center = CGPoint(x: 131, y: 41), radius: CGFloat = 34, line: CGFloat = 5, above: CGFloat = 36

    let state: PowerState
    /// Seconds since the card appeared.
    let time: Double

    private var since: Double { time - Self.contact }
    private var share: Double { Double(state.level) / 100 }
    private var fill: Double { share * Self.ease(since / 1.15) }
    /// The magnet knocks on the ring, which swings back.
    private var knock: Double { since > 0 ? 3.6 * exp(-8 * since) * sin(27 * since) : 0 }
    private var warm: Color { state.isFull ? obGreen : obAmber }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // The light also reaches the strip beside the camera.
            Canvas { context, _ in
                var context = context
                context.translateBy(x: 0, y: Self.above)
                glow(context)
                ring(context)
            }
            .frame(height: ChargeCard.size.height + Self.above).offset(y: -Self.above)
            Hamster(side: 57, asleep: since < 0.1, headOnly: true)
                .scaleEffect(since > 0.1 ? 1 + 0.09 * exp(-6 * (since - 0.1)) * sin(20 * (since - 0.1)) : 1)
                .position(x: Self.center.x + knock, y: Self.center.y)
            Canvas { context, _ in
                cable(context)
                sparks(context)
            }
            .mask {
                LinearGradient(stops: [.init(color: .clear, location: 0.03), .init(color: .black, location: 0.11)],
                               startPoint: .leading, endPoint: .trailing)
            }
            words.padding(.leading, 190)
        }
        .frame(width: ChargeCard.size.width, height: ChargeCard.size.height, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["\(state.level)%", title, details].joined(separator: ", "))
    }

    // MARK: Words

    private var title: String {
        state.isFull ? tr("Заряджено", "Fully charged") : state.isCharging ? tr("Заряджається", "Charging") : tr("Живиться від мережі", "Running on the charger")
    }

    private var details: String {
        var parts = [state.plug == .magSafe ? "MagSafe" : "USB-C"]
        if let watts = state.watts { parts.append(tr("\(watts) Вт", "\(watts) W", "\(watts) Вт")) }
        if let minutes = state.minutes {
            let duration = Self.duration(minutes)
            parts.append(tr("ще \(duration)", "\(duration) left", "осталось \(duration)"))
        }
        return parts.joined(separator: " · ")
    }

    static func duration(_ minutes: Int) -> String {
        let hours = minutes / 60, rest = minutes % 60
        let short = tr("\(rest) хв", "\(rest) min", "\(rest) мин")
        if hours == 0 { return short }
        return tr("\(hours) год", "\(hours) h", "\(hours) ч") + (rest == 0 ? "" : " " + short)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(verbatim: "\(Int((fill * 100).rounded()))").font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                Text(verbatim: "%").font(.system(size: 19, weight: .bold, design: .rounded)).foregroundStyle(PopupInk().opacity(0.6))
                Image(systemName: "bolt.fill").font(.system(size: 15, weight: .bold)).foregroundStyle(warm)
                    .scaleEffect(since > 0 ? 1 + 0.5 * exp(-5 * since) : 0.6).opacity(Self.ease(since / 0.15))
                    .padding(.leading, 6)
            }
            Text(title).font(.system(size: 13.5, weight: .semibold))
            Text(details).font(.system(size: 11.5, weight: .medium)).foregroundStyle(PopupInk().opacity(0.62)).padding(.top, 2)
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .frame(width: 214, height: 82, alignment: .leading)
        .opacity(Self.ease((time - 0.2) / 0.3))
        .offset(x: 10 * (1 - Self.ease((time - 0.2) / 0.4)))
    }

    // MARK: Drawing

    private static func ease(_ value: Double) -> Double {
        let x = min(1, max(0, value))
        return x * x * (3 - 2 * x)
    }

    /// How far the plug still is. It glides closer, then the magnet takes over.
    private var distance: Double {
        if since >= 0 { return -knock }
        let glide = 1 - Self.ease((time - 0.08) / 0.42) * 0.8
        let pull = max(0, (time - 0.5) / (Self.contact - 0.5))
        return 78 * max(0, glide - 0.2 * pull * pull)
    }

    private func arc(from start: Double, to end: Double) -> Path {
        Path {
            $0.addArc(center: CGPoint(x: Self.center.x + knock, y: Self.center.y), radius: Self.radius,
                      startAngle: .degrees(180 + 360 * start), endAngle: .degrees(180 + 360 * end), clockwise: false)
        }
    }

    private func glow(_ c: GraphicsContext) {
        guard since > 0 else { return }
        let middle = CGPoint(x: Self.center.x + knock, y: Self.center.y)
        // A soft light behind the ring that breathes while the Mac charges.
        let calm = 0.16 + 0.05 * sin(since * 2.4)
        let light = calm * Self.ease(since / 0.8) + 0.42 * exp(-4 * since)
        c.fill(Path(ellipseIn: CGRect(x: middle.x - 74, y: middle.y - 74, width: 148, height: 148)),
               with: .radialGradient(Gradient(colors: [warm.opacity(light), warm.opacity(light * 0.35), .clear]),
                                     center: middle, startRadius: 20, endRadius: 74))
        for delay in [0, 0.16] {
            let x = (since - delay) / 0.75
            guard x > 0, x < 1 else { continue }
            let size = Self.radius + 3 + 26 * (1 - (1 - x) * (1 - x))
            c.stroke(Path(ellipseIn: CGRect(x: middle.x - size, y: middle.y - size, width: size * 2, height: size * 2)),
                     with: .color(warm.opacity(0.5 * (1 - x) * (1 - x))), lineWidth: 0.6 + 1.8 * (1 - x))
        }
    }

    private func ring(_ c: GraphicsContext) {
        let middle = CGPoint(x: Self.center.x + knock, y: Self.center.y)
        c.stroke(arc(from: 0, to: 1), with: .color(.white.opacity(0.13)), lineWidth: Self.line)
        guard fill > 0.001 else { return }
        // The seam is right under the plug. The last bit has the first color again, for the round end there.
        let end = min(0.94, max(0.06, share))
        let colors = state.isFull ? [Gradient.Stop(color: obGreen, location: 0), .init(color: obGreen, location: 1)]
            : [.init(color: obAmber, location: 0), .init(color: obGreen, location: end), .init(color: obGreen, location: 0.95),
               .init(color: obAmber, location: 0.97), .init(color: obAmber, location: 1)]
        let paint = GraphicsContext.Shading.conicGradient(Gradient(stops: colors), center: middle, angle: .degrees(180))
        let style = StrokeStyle(lineWidth: Self.line, lineCap: .round)
        c.drawLayer { layer in
            layer.addFilter(.blur(radius: 5))
            layer.opacity = 0.55 + 0.4 * exp(-1.6 * max(0, since - 0.9))
            layer.stroke(arc(from: 0, to: fill), with: paint, style: style)
        }
        c.stroke(arc(from: 0, to: fill), with: paint, style: style)
        // A bright head runs along the ring, later a lighter wave follows it again and again.
        let head = 1 - Self.ease((since - 0.95) / 0.35)
        if head > 0 {
            c.drawLayer { layer in
                layer.opacity = head
                layer.addFilter(.shadow(color: .white, radius: 4))
                layer.stroke(arc(from: max(0, fill - 0.012), to: fill), with: .color(.white), style: StrokeStyle(lineWidth: 4, lineCap: .round))
            }
        }
        let wave = ((since - 1.5) / 1.5).truncatingRemainder(dividingBy: 1)
        if since > 1.5, state.isCharging {
            let from = wave * share
            c.drawLayer { layer in
                layer.addFilter(.blur(radius: 1.2))
                layer.opacity = 0.75 * sin(.pi * wave)
                layer.stroke(arc(from: max(0, from - 0.05), to: from), with: .color(.white), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
        }
    }

    private func cable(_ c: GraphicsContext) {
        let face = Self.center.x - Self.radius - Self.line / 2 - 0.5 - distance, y = Self.center.y
        let usb = state.plug == .usb
        let tail = face - (usb ? 25 : 21)
        let metal = Gradient(colors: [Color(white: 0.97), Color(white: 0.78), Color(white: 0.66)])
        func body(_ rect: CGRect, _ corner: CGFloat, _ gradient: Gradient) {
            c.fill(Path(roundedRect: rect, cornerRadius: corner),
                   with: .linearGradient(gradient, startPoint: CGPoint(x: 0, y: rect.minY), endPoint: CGPoint(x: 0, y: rect.maxY)))
        }
        let cord = Path {
            $0.move(to: CGPoint(x: 4, y: 96))
            $0.addCurve(to: CGPoint(x: tail + 1, y: y), control1: CGPoint(x: 34, y: 94), control2: CGPoint(x: tail - 34, y: y))
        }
        c.stroke(cord, with: .color(Color(white: 0.62)), lineWidth: 4.4)
        c.stroke(cord, with: .color(Color(white: 0.9)), lineWidth: 2.4)
        // The braid of the cable.
        c.stroke(cord, with: .color(Color(white: 0.45).opacity(0.55)), style: StrokeStyle(lineWidth: 4.4, dash: [0.9, 1.7]))

        let white = Gradient(colors: [.white, Color(white: 0.84)])
        if usb {
            body(CGRect(x: face - 8, y: y - 4.5, width: 9, height: 9), 2.5, metal)
            body(CGRect(x: face - 25, y: y - 7.5, width: 18, height: 15), 4.5, white)
            return
        }
        body(CGRect(x: face - 21, y: y - 4, width: 9, height: 8), 2.5, white)
        let plug = CGRect(x: face - 13.5, y: y - 16, width: 13.5, height: 32)
        body(plug, 4.5, metal)
        c.stroke(Path(roundedRect: plug.insetBy(dx: 0.4, dy: 0.4), cornerRadius: 4.2), with: .color(.white.opacity(0.55)), lineWidth: 0.8)
        // The light of the plug: off, a short flash, then the color of the charge.
        let spot = CGPoint(x: plug.midX, y: y)
        let light = CGRect(x: spot.x - 1.6, y: spot.y - 3.2, width: 3.2, height: 6.4)
        guard since > 0 else { return c.fill(Path(roundedRect: light, cornerRadius: 1.6), with: .color(Color(white: 0.42))) }
        let shine = 0.75 + 0.2 * sin(since * 2.4) + 0.6 * exp(-5 * since)
        c.fill(Path(ellipseIn: CGRect(x: spot.x - 11, y: spot.y - 11, width: 22, height: 22)),
               with: .radialGradient(Gradient(colors: [warm.opacity(min(1, shine)), .clear]), center: spot, startRadius: 0, endRadius: 11))
        c.fill(Path(roundedRect: light, cornerRadius: 1.6), with: .color(warm))
        c.fill(Path(roundedRect: light, cornerRadius: 1.6), with: .color(.white.opacity(0.35 + 0.65 * exp(-6 * since))))
    }

    private func sparks(_ c: GraphicsContext) {
        let spot = CGPoint(x: Self.center.x - Self.radius - 2, y: Self.center.y)
        let flash = since / 0.32
        if flash > 0, flash < 1 {
            let size = 10 + 34 * flash
            c.fill(Path(ellipseIn: CGRect(x: spot.x - size, y: spot.y - size, width: size * 2, height: size * 2)),
                   with: .radialGradient(Gradient(colors: [.white.opacity(0.9 * (1 - flash)), warm.opacity(0.5 * (1 - flash)), .clear]),
                                         center: spot, startRadius: 0, endRadius: size))
        }
        let x = since / 0.55
        guard x > 0, x < 1 else { return }
        for (number, angle) in [112.0, 134, 158, 202, 226, 248].enumerated() {
            let way = (17 + 15 * Double(number * 7 % 5) / 4) * (1 - (1 - x) * (1 - x))
            let direction = angle * .pi / 180, size = 1.7 * (1 - x) + 0.3
            let point = CGPoint(x: spot.x + cos(direction) * (8 + way), y: spot.y + sin(direction) * (12 + way))
            c.fill(Path(ellipseIn: CGRect(x: point.x - size, y: point.y - size, width: size * 2, height: size * 2)),
                   with: .color(number % 2 == 0 ? .white : warm))
        }
    }
}
