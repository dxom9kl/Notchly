import AppKit
import SwiftUI

enum HamsterMood: CaseIterable {
    case idle, working, curious, happy, music, asleep

    static func current(_ activity: AgentActivity, playing: Bool) -> Self {
        if activity.codex.asking || activity.claude.asking { return .curious }
        if activity.completed { return .happy }
        if activity.visible { return .working }
        return playing ? .music : .idle
    }
}

/// A small articulated companion in the colors of NotchlyMark. Independent
/// shape layers let the compositor blink, glance and nod without a display link.
struct LiveHamster: View {
    let side: CGFloat
    var mood = HamsterMood.idle
    var moves = true
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        Portrait(mood: mood, moves: moves && !reduced)
            .frame(width: side, height: side).accessibilityHidden(true)
    }

    private struct Portrait: NSViewRepresentable {
        let mood: HamsterMood
        let moves: Bool
        func makeNSView(context: Context) -> Face { Face() }
        func updateNSView(_ face: Face, context: Context) { face.update(mood: mood, moves: moves) }
    }

    final class Face: NSView {
        private let stage = CALayer()
        private var mood: HamsterMood?
        private var moving = false
        private var running = false
        private var small = false
        private var parts: [(layer: CALayer, animation: CAAnimation)] = []
        private let dark = NSColor(srgbRed: 21/255, green: 19/255, blue: 26/255, alpha: 1).cgColor
        private let pearl = NSColor(srgbRed: 244/255, green: 241/255, blue: 234/255, alpha: 1).cgColor
        private let lilac = NSColor(srgbRed: 0.73, green: 0.65, blue: 1, alpha: 1).cgColor
        private let peach = NSColor(srgbRed: 1, green: 0.62, blue: 0.44, alpha: 1).cgColor
        private var line: CGFloat { small ? 3.8 : 2.35 }
        private let square = CGRect(x: 0, y: 0, width: 120, height: 120)
        override var isFlipped: Bool { true }

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            stage.bounds = square
            stage.cornerRadius = 60
            stage.masksToBounds = true
            stage.backgroundColor = dark
            layer?.addSublayer(stage)
        }

        required init?(coder: NSCoder) { nil }

        func update(mood: HamsterMood, moves: Bool) {
            let changed = self.mood != mood
            self.mood = mood
            moving = moves
            if changed { rebuild() }
            else { animate() }
        }

        override func layout() {
            super.layout()
            let side = min(bounds.width, bounds.height)
            guard side > 0 else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            stage.position = CGPoint(x: bounds.midX, y: bounds.midY)
            stage.setAffineTransform(.init(scaleX: side / 120, y: side / 120))
            if small != (side < 34) { small = side < 34; rebuild() }
            CATransaction.commit()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
            center.removeObserver(self, name: .NSProcessInfoPowerStateDidChange, object: nil)
            if let window {
                center.addObserver(self, selector: #selector(animate), name: NSWindow.didChangeOcclusionStateNotification, object: window)
                center.addObserver(self, selector: #selector(animate), name: .NSProcessInfoPowerStateDidChange, object: nil)
            }
            animate()
        }

        @objc private func animate() {
            let active = moving && window?.occlusionState.contains(.visible) == true && !ProcessInfo.processInfo.isLowPowerModeEnabled
            guard active != running else { return }
            running = active
            let time = CACurrentMediaTime()
            for (layer, motion) in parts {
                if active {
                    motion.beginTime = layer.convertTime(time, from: nil)
                    layer.add(motion, forKey: (motion as? CAPropertyAnimation)?.keyPath)
                } else { layer.removeAllAnimations() }
            }
        }

        private func motion(_ layer: CALayer, _ key: String, _ seconds: Double,
                            _ values: [Double], at times: [Double]? = nil) {
            let animation = CAKeyframeAnimation(keyPath: key)
            animation.duration = seconds
            animation.values = values.map(NSNumber.init(value:))
            animation.keyTimes = times?.map(NSNumber.init(value:))
            animation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: values.count - 1)
            animation.repeatCount = .infinity
            parts.append((layer, animation))
        }

        private func group(_ parent: CALayer, around pivot: CGPoint) -> CALayer {
            let part = CALayer()
            part.bounds = square
            part.anchorPoint = CGPoint(x: pivot.x / 120, y: pivot.y / 120)
            part.position = pivot
            parent.addSublayer(part)
            return part
        }

        private func draw(_ layer: CALayer, _ path: CGPath, fill: CGColor? = nil, stroke: CGColor? = nil, width: CGFloat? = nil) {
            let shape = CAShapeLayer()
            shape.frame = square
            shape.path = path
            shape.fillColor = fill
            shape.strokeColor = stroke
            shape.lineCap = .round
            shape.lineJoin = .round
            shape.lineWidth = width ?? line
            layer.addSublayer(shape)
        }

        private func path(_ work: (CGMutablePath) -> Void) -> CGPath {
            let p = CGMutablePath()
            work(p)
            return p
        }

        private func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGPath {
            CGPath(ellipseIn: CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h), transform: nil)
        }

        private func rebuild() {
            guard let mood else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            stage.sublayers?.forEach { $0.removeFromSuperlayer() }
            parts.removeAll(keepingCapacity: true)
            running = false
            let head = group(stage, around: .init(x: 60, y: 72))
            if mood == .curious {
                head.setAffineTransform(.init(rotationAngle: -0.11))
                motion(head, "transform.rotation.z", 4.4, [-0.11, 0.055, -0.17, -0.11], at: [0, 0.15, 0.38, 1])
            } else if mood == .music {
                motion(head, "transform.rotation.z", 1.6, [0, -0.075, 0, 0.075, 0])
                motion(head, "position.y", 0.8, [72, 75, 70, 72])
            } else if mood == .happy {
                motion(head, "position.y", 2.2, [72, 75, 65, 73, 70, 72, 72], at: [0, 0.08, 0.19, 0.29, 0.4, 0.55, 1])
                motion(head, "transform.rotation.z", 2.2, [0, -0.08, 0.13, -0.05, 0, 0],
                       at: [0, 0.09, 0.22, 0.36, 0.52, 1])
            } else if mood == .idle {
                // A slow stretch with both paws, then back to quiet breathing.
                motion(head, "position.y", 12, [72, 70, 73, 72, 70, 73, 75, 65, 66, 73, 72],
                       at: [0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.62, 0.67, 0.72, 0.78, 1])
            } else {
                motion(head, "position.y", mood == .asleep ? 4.2 : 3.6, [72, 70, 73, 72])
            }
            drawHead(head, mood)
            for right in [false, true] { drawEye(head, right: right, mood: mood) }
            drawMuzzle(head)
            if mood == .music { headphones(head) }
            if !small { paws(mood) }
            draw(stage, oval(60, 60, 117, 117), stroke: pearl, width: small ? 4 : 2)
            animate()
        }

        private func drawHead(_ head: CALayer, _ mood: HamsterMood) {
            for x: CGFloat in [33, 87] {
                let ear = group(head, around: .init(x: x, y: 40))
                draw(ear, oval(x, 31, 22, 27), fill: dark, stroke: pearl)
                draw(ear, oval(x, 31, 11, 16), fill: mood == .music ? lilac : peach.copy(alpha: 0.74))
                if mood == .happy {
                    let direction = x < 60 ? -1.0 : 1.0
                    motion(ear, "transform.rotation.z", 2.2, [0, 0.35 * direction, -0.13 * direction, 0.16 * direction, 0, 0],
                           at: [0, 0.13, 0.24, 0.32, 0.45, 1])
                } else if x < 60 && mood != .asleep {
                    motion(ear, "transform.rotation.z", 6.4, [0, 0, -0.26, 0.08, -0.13, 0, 0],
                           at: [0, 0.49, 0.51, 0.54, 0.56, 0.58, 1])
                }
            }
            let cheeks = path { p in
                p.move(to: .init(x: 23, y: 53))
                p.addCurve(to: .init(x: 97, y: 53), control1: .init(x: 17, y: 20), control2: .init(x: 103, y: 20))
                p.addCurve(to: .init(x: 85, y: 93), control1: .init(x: 115, y: 58), control2: .init(x: 108, y: 92))
                p.addQuadCurve(to: .init(x: 60, y: 92), control: .init(x: 76, y: 96))
                p.addQuadCurve(to: .init(x: 35, y: 93), control: .init(x: 44, y: 96))
                p.addCurve(to: .init(x: 23, y: 53), control1: .init(x: 12, y: 92), control2: .init(x: 5, y: 58))
            }
            draw(head, cheeks, fill: dark, stroke: pearl)
            if !small && mood != .music {
                draw(head, oval(100, 39, 6, 6), fill: dark, stroke: pearl, width: 1.6)
            }
        }

        private func drawEye(_ head: CALayer, right: Bool, mood: HamsterMood) {
            let x: CGFloat = right ? 78 : 42
            let dir: CGFloat = right ? -1 : 1
            let closed = mood == .asleep || mood == .happy || mood == .music
            if closed {
                draw(head, path { p in
                    p.move(to: .init(x: x - 8, y: 57))
                    p.addQuadCurve(to: .init(x: x + 8, y: 57), control: .init(x: x, y: mood == .asleep ? 66 : 47))
                }, stroke: pearl, width: small ? 5 : 3.2)
            } else {
                let eye = group(head, around: .init(x: x, y: 57))
                let curious = mood == .curious
                let eyePath = path { p in
                    p.move(to: .init(x: x - dir * 10, y: curious ? 53 : 51))
                    p.addQuadCurve(to: .init(x: x + dir * 10, y: 55), control: .init(x: x, y: curious ? 44 : 55))
                    p.addCurve(to: .init(x: x - dir * 10, y: curious ? 53 : 51),
                               control1: .init(x: x + dir * 8, y: 69), control2: .init(x: x - dir * 10, y: 68))
                }
                draw(eye, eyePath, fill: pearl)
                let gaze = group(eye, around: .init(x: x, y: 57))
                draw(gaze, oval(x + (curious ? 2 : 0), 57, 8, 8), fill: dark)
                if !small { draw(gaze, oval(x + 1, 55.5, 2.3, 2.3), fill: pearl) }
                let pivot = Double(x)
                motion(gaze, "position.x", mood == .working ? 2.5 : 6.2,
                       [pivot, pivot, pivot + 2, pivot + 2, pivot - 2, pivot - 2, pivot],
                       at: [0, 0.22, 0.26, 0.58, 0.62, 0.93, 1])
                motion(eye, "transform.scale.y", 7.6, [1, 1, 0.12, 1, 1, 0.12, 1, 1, 0.12, 1, 1],
                       at: [0, 0.18, 0.193, 0.212, 0.68, 0.691, 0.706, 0.726, 0.737, 0.751, 1])
            }
            if !small && mood != .asleep {
                let y: CGFloat = right && mood == .curious ? 38 : 43
                draw(head, path { p in
                    p.move(to: .init(x: x - 9 * dir, y: y))
                    p.addQuadCurve(to: .init(x: x + 9 * dir, y: y + 3), control: .init(x: x, y: y - 2))
                }, stroke: pearl, width: 2.1)
            }
        }

        private func drawMuzzle(_ head: CALayer) {
            for sign: CGFloat in [-1, 1] {
                let whiskers = path { p in
                    for row in (small ? [0] : [-1, 0, 1]) {
                        let dy = CGFloat(row)
                        p.move(to: .init(x: 60 + sign * 11, y: 68 + 2 * dy))
                        p.addLine(to: .init(x: 60 + sign * 32, y: 68 + 5 * dy))
                    }
                }
                draw(head, whiskers, stroke: pearl, width: small ? 3.0 : 1.35)
                draw(head, CGPath(roundedRect: .init(x: sign < 0 ? 55 : 60.7, y: 74, width: 4.3, height: 7),
                                  cornerWidth: 1, cornerHeight: 1, transform: nil), fill: pearl)
            }
            draw(head, oval(60, 65, 7.5, 5.5), fill: pearl)
            draw(head, path { p in
                p.move(to: .init(x: 60, y: 66))
                p.addLine(to: .init(x: 60, y: 74))
                p.move(to: .init(x: 44, y: 72))
                p.addQuadCurve(to: .init(x: 76, y: 72), control: .init(x: 60, y: 78))
            }, stroke: pearl, width: small ? 3 : 1.8)
        }

        private func headphones(_ head: CALayer) {
            draw(head, path { p in
                p.move(to: .init(x: 13, y: 53))
                p.addCurve(to: .init(x: 107, y: 53), control1: .init(x: 14, y: -9), control2: .init(x: 106, y: -9))
            }, stroke: lilac, width: 5)
            for x: CGFloat in [14, 106] {
                let pad = CGPath(roundedRect: .init(x: x - 8, y: 45, width: 16, height: 30),
                                 cornerWidth: 6, cornerHeight: 6, transform: nil)
                draw(head, pad, fill: lilac, stroke: dark, width: 2)
                draw(head, oval(x - 2.5, 57, 2.8, 13), fill: pearl)
            }
        }

        private func paws(_ mood: HamsterMood) {
            if mood == .working {
                draw(stage, CGPath(roundedRect: .init(x: 24, y: 95, width: 72, height: 22),
                                   cornerWidth: 6, cornerHeight: 6, transform: nil), fill: dark, stroke: lilac)
                draw(stage, oval(60, 104, 5, 5), fill: lilac)
            }
            for x: CGFloat in [38, 82] {
                let paw = group(stage, around: .init(x: x, y: 104))
                draw(paw, oval(x, 98, 21, 14), fill: dark, stroke: pearl)
                for finger in [x - 3, x + 3] {
                    draw(paw, path { p in
                        p.move(to: .init(x: finger, y: 100))
                        p.addLine(to: .init(x: finger, y: 104))
                    }, stroke: pearl, width: 1.5)
                }
                if mood == .working {
                    let up = x < 60 ? 99.0 : 104.0
                    let down = x < 60 ? 104.0 : 99.0
                    motion(paw, "position.y", 1.9, [up, down, up, down, up, down, up, up], at: [0, 0.12, 0.22, 0.31, 0.49, 0.63, 0.74, 1])
                } else if mood == .idle {
                    let direction = x < 60 ? -1.0 : 1.0
                    motion(paw, "position.y", 12, [104, 104, 85, 86, 105, 104, 104],
                           at: [0, 0.62, 0.67, 0.72, 0.78, 0.8, 1])
                    motion(paw, "position.x", 12, [Double(x), Double(x), Double(x) + 9 * direction, Double(x), Double(x)],
                           at: [0, 0.62, 0.7, 0.78, 1])
                } else if mood == .happy && x > 60 {
                    motion(paw, "position.y", 2.2, [104, 88, 92, 87, 94, 104, 104], at: [0, 0.14, 0.24, 0.34, 0.46, 0.62, 1])
                    motion(paw, "transform.rotation.z", 2.2, [0, 0.39, -0.26, 0.46, -0.4, 0, 0], at: [0, 0.14, 0.24, 0.34, 0.46, 0.62, 1])
                }
            }
        }
    }
}
