import AppKit

/// Names live in the same preference as SF Symbols. The prefix keeps the two sets disjoint.
enum AwakeMark: String, CaseIterable {
    case hamster = "notchly.awake.hamster"
    case orbit = "notchly.awake.orbit"
    case coffee = "notchly.awake.coffee"
    case pixels = "notchly.awake.pixels"
    case notch = "notchly.awake.notch"
    case eye = "notchly.awake.eye"

    var title: String {
        switch self {
        case .hamster: tr("Хом’як", "Hamster", "Хомяк")
        case .orbit: tr("Орбіта", "Orbit", "Орбита")
        case .coffee: tr("Кава", "Coffee", "Кофе")
        case .pixels: tr("Пікселі", "Pixels", "Пиксели")
        case .notch: tr("Виріз", "Notch", "Чёлка")
        case .eye: tr("Око", "Eye", "Глаз")
        }
    }

    struct State: Equatable {
        let active: Bool
        let percent: Int

        init(active: Bool = false, remainingFraction: Double? = nil) {
            self.active = active
            // Quantize to the resolution of the ring. An active job without a timer has a full ring.
            let value = remainingFraction.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil } ?? 1
            percent = active ? max(1, Int((value * 100).rounded())) : 0
        }
    }

    func preview(_ state: State, side: CGFloat = 22) -> NSImage {
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { area in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(in: area, context: context, state: state, color: NSColor.black.cgColor)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = title
        return image
    }

    /// Draw directly into the existing status item. All designs use the same 24-unit coordinate space.
    func draw(in area: CGRect, context c: CGContext, state: State, color: CGColor) {
        c.saveGState()
        defer { c.restoreGState() }
        c.translateBy(x: area.minX, y: area.maxY)
        c.scaleBy(x: area.width / 24, y: -area.height / 24)
        c.setFillColor(color)
        c.setStrokeColor(color)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        c.setLineWidth(2)
        switch self {
        case .hamster:
            face(c, active: state.active)
        case .orbit:
            let track = CGRect(x: 1.5, y: 1.5, width: 21, height: 21)
            c.saveGState()
            c.setAlpha(0.32)
            c.strokeEllipse(in: track)
            c.restoreGState()
            if state.percent == 100 {
                c.strokeEllipse(in: track)
            } else if state.active {
                let angle = CGFloat(state.percent) * 2 * .pi / 100
                c.addArc(center: CGPoint(x: 12, y: 12), radius: 10.5, startAngle: -.pi / 2,
                         endAngle: angle - .pi / 2, clockwise: false)
                c.strokePath()
            }
            c.translateBy(x: 4, y: 4)
            c.scaleBy(x: 2 / 3, y: 2 / 3)
            face(c, active: state.active)
        case .coffee:
            c.move(to: CGPoint(x: 3, y: 9))
            c.addLine(to: CGPoint(x: 17, y: 9))
            c.addArc(center: CGPoint(x: 10, y: 14), radius: 7, startAngle: 0, endAngle: .pi, clockwise: false)
            c.closePath()
            c.drawPath(using: state.active ? .fillStroke : .stroke)
            c.move(to: CGPoint(x: 17, y: 10))
            c.addArc(center: CGPoint(x: 19, y: 13), radius: 3, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
            c.addLine(to: CGPoint(x: 17, y: 16))
            if state.active {
                for x: CGFloat in [7, 13] {
                    c.move(to: CGPoint(x: x, y: 6))
                    c.addCurve(to: CGPoint(x: x, y: 2), control1: CGPoint(x: x - 2, y: 4), control2: CGPoint(x: x + 1, y: 3.6))
                }
            }
            c.strokePath()
        case .pixels:
            let rows = [0b011000110, 0b111111111, 0b011111110,
                        state.active ? 0b110111011 : 0b111111111, 0b110111011,
                        0b111101111, 0b011111110, 0b001111100]
            c.setShouldAntialias(false)
            for (y, row) in rows.enumerated() {
                for x in 0..<9 where row & (1 << x) != 0 {
                    c.fill(CGRect(x: 1.2 + CGFloat(x) * 2.4, y: 2.4 + CGFloat(y) * 2.4, width: 2.4, height: 2.4))
                }
            }
        case .notch:
            c.addLines(between: [CGPoint(x: 1.8, y: 6.5), CGPoint(x: 22.2, y: 6.5)])
            c.move(to: CGPoint(x: 4, y: 6.5))
            c.addLine(to: CGPoint(x: 4, y: 12))
            c.addQuadCurve(to: CGPoint(x: 9.5, y: 17), control: CGPoint(x: 4, y: 17))
            c.addLine(to: CGPoint(x: 14.5, y: 17))
            c.addQuadCurve(to: CGPoint(x: 20, y: 12), control: CGPoint(x: 20, y: 17))
            c.addLine(to: CGPoint(x: 20, y: 6.5))
            c.strokePath()
            eyes(c, active: state.active)
        case .eye:
            c.move(to: CGPoint(x: 1.5, y: state.active ? 12 : 10))
            if state.active {
                c.addQuadCurve(to: CGPoint(x: 22.5, y: 12), control: CGPoint(x: 12, y: -3))
                c.addQuadCurve(to: CGPoint(x: 1.5, y: 12), control: CGPoint(x: 12, y: 27))
                c.closePath()
            } else {
                c.addQuadCurve(to: CGPoint(x: 22.5, y: 10), control: CGPoint(x: 12, y: 21))
                for x: CGFloat in [6, 12, 18] {
                    let y: CGFloat = x == 12 ? 15.5 : 13.5
                    c.move(to: CGPoint(x: x, y: y))
                    c.addLine(to: CGPoint(x: x + (x - 12) / 3, y: y + 3))
                }
            }
            c.strokePath()
            if state.active { c.fillEllipse(in: CGRect(x: 8, y: 8, width: 8, height: 8)) }
        }
    }

    private func face(_ c: CGContext, active: Bool) {
        c.move(to: CGPoint(x: 3.5, y: 9))
        c.addCurve(to: CGPoint(x: 9, y: 5), control1: CGPoint(x: 0.5, y: 4), control2: CGPoint(x: 6.3, y: 1))
        c.addQuadCurve(to: CGPoint(x: 15, y: 5), control: CGPoint(x: 12, y: 4))
        c.addCurve(to: CGPoint(x: 20.5, y: 9), control1: CGPoint(x: 17.7, y: 1), control2: CGPoint(x: 23.5, y: 4))
        c.addCurve(to: CGPoint(x: 12, y: 21), control1: CGPoint(x: 25, y: 17), control2: CGPoint(x: 19, y: 21))
        c.addCurve(to: CGPoint(x: 3.5, y: 9), control1: CGPoint(x: 5, y: 21), control2: CGPoint(x: -1, y: 17))
        c.closePath()
        c.strokePath()
        eyes(c, active: active)
        c.addLines(between: [CGPoint(x: 10, y: 15), CGPoint(x: 14, y: 15), CGPoint(x: 12, y: 17.4)])
        c.fillPath()
    }

    private func eyes(_ c: CGContext, active: Bool) {
        c.setLineWidth(1.6)
        for x: CGFloat in [8, 16] {
            if active {
                c.fillEllipse(in: CGRect(x: x - 1.4, y: 10.1, width: 2.8, height: 2.8))
            } else {
                c.move(to: CGPoint(x: x - 1.4, y: 12))
                c.addQuadCurve(to: CGPoint(x: x + 1.4, y: 12), control: CGPoint(x: x, y: 13.6))
                c.strokePath()
            }
        }
    }
}
