import SwiftUI

/// Drops out of the notch when a charger is connected: the plug snaps on and wakes the hamster up.
struct PowerCard: View {
    let state: PowerState
    var still = false
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var elapsed = 0.0

    var body: some View {
        if still || reduced || ProcessInfo.processInfo.isLowPowerModeEnabled {
            PowerScene(state: state, time: PowerScene.end, compact: compact)
        } else {
            // One finite interpolation. Late wattage updates don't restart the
            // connection, and keeping the finished card open costs no ticks.
            PowerScene(state: state, time: elapsed, compact: compact)
                .onAppear {
                    withAnimation(.linear(duration: PowerScene.end)) { elapsed = PowerScene.end }
                }
        }
    }
}

/// One moment of the animation. It depends only on the time, so any moment can be drawn on its own.
struct PowerScene: View, Animatable {
    /// When the magnet pulls the plug in.
    static let contact = 0.64
    static let end = contact + 1.65
    private static let center = CGPoint(x: 131, y: 41), radius: CGFloat = 34, line: CGFloat = 5, above: CGFloat = 36

    let state: PowerState
    /// Seconds since the card appeared.
    var time: Double
    var compact = false
    var animatableData: Double {
        get { time }
        set { time = newValue }
    }

    private var since: Double { min(time, Self.end) - Self.contact }
    private var share: Double { Double(state.level) / 100 }
    private var fill: Double { share * Self.ease(since / 1.15) }
    /// The magnet knocks on the ring, which swings back.
    private var knock: Double { since > 0 ? 4.6 * exp(-10 * since) * sin(31 * since) : 0 }
    private var warm: Color { state.isFull ? obGreen : obAmber }

    private var size: CGSize { compact ? NotchCard.compactSize : ChargeCard.size }

    // A sleepy tilt as the plug snaps in, then a quick double take at the cable.
    private var tilt: Double {
        guard since > 0, since < 1.1 else { return 0 }
        return 11 * sin(12 * since) * exp(-3.6 * since)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if compact {
                // Fit just the animation, keeping type at its native scale. The
                // glow stays within the same bounds as other compact notices.
                artwork
                    .scaleEffect(0.74, anchor: .topLeading)
                    .offset(x: 3, y: 2.5)
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                    .clipped()
            } else {
                artwork
            }
            words.padding(.leading, compact ? 144 : 190)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .foregroundStyle(PopupInk())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["\(state.level)%", title, details].joined(separator: ", "))
    }

    private var artwork: some View {
        ZStack(alignment: .topLeading) {
            // The light also reaches the strip beside the camera.
            Canvas { context, _ in
                var context = context
                context.translateBy(x: 0, y: Self.above)
                glow(context)
                ring(context)
            }
            .frame(width: 210, height: ChargeCard.size.height + Self.above).offset(y: -Self.above)
            Hamster(side: 57, asleep: since < 0.1, headOnly: true)
                .rotationEffect(.degrees(tilt))
                .scaleEffect(since > 0.1 ? 1 + 0.09 * exp(-6 * (since - 0.1)) * sin(20 * (since - 0.1)) : 1)
                .position(x: Self.center.x + knock, y: Self.center.y)
            Canvas { context, _ in
                cable(context)
                sparks(context)
            }
            .frame(width: 210)
            .mask {
                LinearGradient(stops: [.init(color: .clear, location: 0.05), .init(color: .black, location: 0.18)],
                               startPoint: .leading, endPoint: .trailing)
            }
        }
        .frame(width: ChargeCard.size.width, height: ChargeCard.size.height, alignment: .topLeading)
        .allowsHitTesting(false)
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
                Text(verbatim: "\(Int((fill * 100).rounded()))").font(.system(size: compact ? 21 : 34, weight: .bold, design: .rounded)).monospacedDigit()
                Text(verbatim: "%").font(.system(size: compact ? 14 : 19, weight: .bold, design: .rounded)).foregroundStyle(PopupInk().opacity(0.6))
                Image(systemName: "bolt.fill").font(.system(size: 15, weight: .bold)).foregroundStyle(warm)
                    .scaleEffect(since > 0 ? 1 + 0.5 * exp(-5 * since) : 0.6).opacity(Self.ease(since / 0.15))
                    .padding(.leading, 6)
            }
            Text(title).font(.system(size: 13.5, weight: .semibold))
            Text(details).font(.system(size: 11.5, weight: .medium)).foregroundStyle(PopupInk().opacity(0.62)).padding(.top, 2)
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .frame(width: compact ? 202 : 214, height: compact ? size.height : 82, alignment: .leading)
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
        // A tiny hesitation before the last 18 points accelerate into contact.
        let glide = 78 - 62 * Self.ease((time - 0.08) / 0.35)
        let tension = 2 * Self.ease((time - 0.43) / 0.09)
        let pull = max(0, (time - 0.52) / (Self.contact - 0.52))
        return glide + tension - 18 * pull * pull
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
        let light = 0.16 * Self.ease(since / 0.8) + 0.42 * exp(-4 * since)
        c.fill(Path(ellipseIn: CGRect(x: middle.x - 74, y: middle.y - 74, width: 148, height: 148)),
               with: .radialGradient(Gradient(colors: [warm.opacity(light), warm.opacity(light * 0.35), .clear]),
                                     center: middle, startRadius: 20, endRadius: 74))
        for delay in [0, 0.13] {
            let x = (since - delay) / 0.58
            guard x > 0, x < 1 else { continue }
            let size = Self.radius + 2 + 16 * (1 - (1 - x) * (1 - x))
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
        let track = arc(from: 0, to: fill)
        // Feather a single path locally instead of filtering the whole canvas.
        var halo = c
        for (width, alpha): (CGFloat, Double) in [(17, 0.045), (12, 0.085), (8, 0.14)] {
            halo.opacity = alpha * (1 + 0.65 * exp(-2 * since))
            halo.stroke(track, with: paint, style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
        c.stroke(track, with: paint, style: style)
        // The current races up the ring, followed by one soft glint.
        let head = 1 - Self.ease((since - 0.95) / 0.35)
        if head > 0 {
            let angle = Double.pi + 2 * Double.pi * fill
            let point = CGPoint(x: middle.x + Self.radius * cos(angle), y: middle.y + Self.radius * sin(angle))
            c.fill(Path(ellipseIn: CGRect(x: point.x - 9, y: point.y - 9, width: 18, height: 18)),
                   with: .radialGradient(Gradient(colors: [.white.opacity(head), .clear]), center: point, startRadius: 1, endRadius: 9))
            c.stroke(arc(from: max(0, fill - 0.012), to: fill), with: .color(.white.opacity(head)),
                     style: StrokeStyle(lineWidth: 4, lineCap: .round))
        }
        let wave = (since - 0.9) / 0.72
        if wave > 0, wave < 1, state.isCharging {
            let to = wave * share
            c.stroke(arc(from: max(0, to - 0.06), to: to), with: .color(.white.opacity(0.68 * sin(.pi * wave))),
                     style: StrokeStyle(lineWidth: 3, lineCap: .round))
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
        // Both USB-C and MagSafe use the exact same moving Bézier as the braid.
        let pulse = (since + 0.33) / 0.34
        if pulse > 0, pulse < 1.22 {
            let front = min(1, pulse)
            let glow = cord.trimmedPath(from: max(0, pulse - 0.34), to: front)
            let core = cord.trimmedPath(from: max(0, pulse - 0.22), to: front)
            let energy = Self.ease(pulse / 0.3) * (1 - Self.ease((pulse - 0.92) / 0.3))
            c.stroke(glow, with: .color(.white.opacity(0.11 * energy)), style: StrokeStyle(lineWidth: 10, lineCap: .round))
            c.stroke(glow, with: .color(.white.opacity(0.48 * energy)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            c.stroke(core, with: .color(.white.opacity(energy)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        }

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
        let shine = 0.75 + 0.6 * exp(-5 * since)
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
        // Brief, staggered white glints leap from the connector to the ring.
        guard since > 0, since < 1.3 else { return }
        for (x, y, delay, radius): (CGFloat, CGFloat, Double, CGFloat) in [
            (82, 21, 0, 5), (72, 61, 0.08, 3.8), (68, 30, 0.12, 2.4),
            (159, 13, 0.54, 4.7), (174, 32, 0.68, 3.1), (164, 65, 0.81, 3.7)
        ] {
            let phase = (since - delay) / 0.48
            guard phase > 0, phase < 1 else { continue }
            let pulse = sin(.pi * phase)
            let center = CGPoint(x: x, y: y - phase * 5)
            let r = radius * pulse
            var star = Path()
            star.move(to: CGPoint(x: x, y: center.y - r))
            star.addQuadCurve(to: CGPoint(x: x + 0.8 * r, y: center.y), control: center)
            star.addQuadCurve(to: CGPoint(x: x, y: center.y + r), control: center)
            star.addQuadCurve(to: CGPoint(x: x - 0.8 * r, y: center.y), control: center)
            star.addQuadCurve(to: CGPoint(x: x, y: center.y - r), control: center)
            c.stroke(star, with: .color(.white.opacity(0.23 * pulse)), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            c.fill(star, with: .color(.white.opacity(pulse)))
        }
    }
}
